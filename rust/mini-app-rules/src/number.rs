use std::fmt::Write;
const LIMIT: f64 = 9_223_372_036_854_775_808.0;
const WIDEST_EXACT: f64 = 9_007_199_254_740_992.0;
const LONGEST_PLAIN_TOKEN: usize = 17;
const MOST_PLAIN_DIGITS: usize = 19;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Number {
    Signed(i64),
    Unsigned(u64),
    Double(f64),
    Decimal { negative: bool, mantissa: u128, exponent: i32 },
}

pub fn exact(value: f64) -> Option<i64> {
    (value == value.trunc() && (-LIMIT..LIMIT).contains(&value)).then_some(value as i64)
}

/// How many digits after the point the exact decimal expansion of a finite, nonzero `value` has:
/// its count of fractional binary digits.
fn fraction_digits(value: f64) -> i32 {
    let bits = value.to_bits();
    let mantissa = (bits & ((1 << 52) - 1)) | (1 << 52);
    let lowest = (bits >> 52 & 0x7ff) as i32 - 1075 + mantissa.trailing_zeros() as i32;
    (-lowest).max(0)
}

pub fn description(value: f64) -> String {
    // Between 1e-4 and 2^53 the scientific spelling would only tell us the exponent is -4 or more.
    // The longer re-rendering of the fixed form below differs from the shortest one only when the
    // exact value ends in a 5 just past the shortest digits (a tie), which `fraction_digits` spots.
    if value == 0.0 || (value.abs() >= 1e-4 && value.abs() <= WIDEST_EXACT) {
        let mut fixed = value.to_string();
        let places = fixed.split_once('.').map_or(0, |(_, fraction)| fraction.len());
        if value != 0.0 && fraction_digits(value) == places as i32 + 1 {
            let even = format!("{value:.places$}");
            if even.parse() == Ok(value) {
                fixed = even;
            }
        }
        if !fixed.contains('.') {
            fixed.push_str(".0");
        }
        return fixed;
    }
    let scientific = format!("{value:e}");
    let Some((digits, exponent)) = scientific.split_once('e') else {
        return scientific;
    };
    let exponent: i32 = exponent.parse().unwrap_or(0);
    if value == 0.0 || (exponent >= -4 && value.abs() <= WIDEST_EXACT) {
        let mut fixed = value.to_string();
        let places = fixed.split_once('.').map_or(0, |(_, fraction)| fraction.len());
        let even = format!("{value:.places$}");
        if even.parse() == Ok(value) {
            fixed = even;
        }
        return if fixed.contains('.') { fixed } else { format!("{fixed}.0") };
    }
    let sign = if exponent < 0 { '-' } else { '+' };
    format!("{digits}e{sign}{:02}", exponent.unsigned_abs())
}

pub fn inset(value: f64) -> String {
    if !value.is_finite() {
        return "0".to_owned();
    }
    exact(value).map_or_else(|| description(value), |whole| whole.to_string())
}

impl Number {
    pub fn parse(token: &str) -> Option<Self> {
        let negative = token.starts_with('-');
        let whole = !token.contains(['.', 'e', 'E']);
        if whole {
            if negative && token.len() <= MOST_PLAIN_DIGITS {
                return token.parse().ok().map(Self::Signed);
            }
            if !negative && let Ok(value) = token.parse::<u64>() {
                return Some(i64::try_from(value).map_or(Self::Unsigned(value), Self::Signed));
            }
        }
        let digits = token.split(['e', 'E']).next()?.bytes().filter(u8::is_ascii_digit).count();
        let long = if token.contains('.') { token.len() > LONGEST_PLAIN_TOKEN } else { digits > MOST_PLAIN_DIGITS };
        if (long || whole)
            && let Some(decimal) = Self::decimal(token)
        {
            return Some(decimal);
        }
        token.parse().ok().map(Self::Double)
    }

    fn decimal(token: &str) -> Option<Self> {
        let negative = token.starts_with('-');
        let (body, power) = token.trim_start_matches('-').split_once(['e', 'E']).unwrap_or((token, "0"));
        let body = body.trim_start_matches('-');
        let mut exponent: i64 = power.parse().ok()?;
        let mut mantissa: u128 = 0;
        let mut full = false;
        let mut fraction = false;
        for byte in body.bytes() {
            if byte == b'.' {
                fraction = true;
                continue;
            }
            let next = mantissa.checked_mul(10).and_then(|ten| ten.checked_add(u128::from(byte - b'0')));
            match next {
                Some(next) if !full => {
                    mantissa = next;
                    exponent = exponent.checked_sub(i64::from(fraction))?;
                }
                _ => {
                    full = true;
                    exponent = exponent.checked_add(i64::from(!fraction))?;
                }
            }
        }
        while mantissa != 0 && mantissa.checked_rem(10) == Some(0) {
            mantissa /= 10;
            exponent = exponent.checked_add(1)?;
        }
        let exponent = i32::try_from(exponent).ok().filter(|power| (-128..=127).contains(power))?;
        Some(Self::Decimal { negative, mantissa, exponent })
    }

    pub fn double(self) -> f64 {
        match self {
            Self::Signed(value) => value as f64,
            Self::Unsigned(value) => value as f64,
            Self::Double(value) => value,
            Self::Decimal { negative, mantissa, exponent } => {
                let words = (0..8).rev().map(|at| (mantissa >> (16 * at)) as u16);
                let mut value = words.fold(0.0, |value, word| value * 65536.0 + f64::from(word));
                for _ in 0..exponent.unsigned_abs() {
                    value = if exponent < 0 { value / 10.0 } else { value * 10.0 };
                }
                if negative && mantissa != 0 { -value } else { value }
            }
        }
    }

    pub fn write(self, out: &mut String) {
        match self {
            Self::Signed(value) => {
                let _ = write!(out, "{value}");
            }
            Self::Unsigned(value) => {
                let _ = write!(out, "{value}");
            }
            Self::Double(value) => out.push_str(description(value).trim_end_matches(".0")),
            Self::Decimal { mantissa: 0, .. } => out.push('0'),
            Self::Decimal { negative, mantissa, exponent } => {
                let digits = mantissa.to_string();
                let places = exponent.unsigned_abs() as usize;
                if negative {
                    out.push('-');
                }
                if exponent >= 0 {
                    out.push_str(&digits);
                    out.extend(std::iter::repeat_n('0', places));
                } else if digits.len() > places {
                    let (whole, fraction) = digits.split_at(digits.len() - places);
                    out.push_str(whole);
                    out.push('.');
                    out.push_str(fraction);
                } else {
                    out.push_str("0.");
                    out.extend(std::iter::repeat_n('0', places - digits.len()));
                    out.push_str(&digits);
                }
            }
        }
    }
}
