const LONGEST_PLAIN_DIGITS: usize = 17;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Number {
    Signed(i64),
    Unsigned(u64),
    Double(f64),
    Decimal { negative: bool, mantissa: u128, exponent: i32 },
}

impl Number {
    pub fn parse(token: &str, apple: bool) -> Option<Self> {
        let negative = token.starts_with('-');
        let whole = !token.contains(['.', 'e', 'E']);
        if whole {
            if negative && let Ok(value) = token.parse() {
                return Some(Self::Signed(value));
            }
            if !negative && let Ok(value) = token.parse::<u64>() {
                return Some(i64::try_from(value).map_or(Self::Unsigned(value), Self::Signed));
            }
        }
        let long = if apple {
            has_more_digits(token)?
        } else {
            let (mantissa, exponent) = token.split_once('e').unwrap_or((token, ""));
            let is_unusual = token.contains('E')
                || exponent.trim_start_matches('-').starts_with(['+', '0'])
                || !exponent.is_empty() && exponent.parse::<i8>().is_err();
            !is_unusual && mantissa.len() > LONGEST_PLAIN_DIGITS
        };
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
        i8::try_from(exponent).ok()?;
        while mantissa != 0 && mantissa.checked_rem(10) == Some(0) && exponent < 127 {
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
}

impl Number {
    pub fn cast(self) -> Option<f64> {
        match self {
            Self::Signed(value) => Some(value as f64),
            Self::Unsigned(value) => (value as f64 as u128 == u128::from(value)).then_some(value as f64),
            Self::Double(0.0) => Some(0.0),
            Self::Double(value) => value.is_finite().then_some(value),
            Self::Decimal { .. } => Some(self.double()).filter(|value| value.is_finite()),
        }
    }
}

/// Apple counts the digits of the mantissa, without sign, point and a leading `0.`.
fn has_more_digits(token: &str) -> Option<bool> {
    let mantissa = token.split(['e', 'E']).next()?.trim_start_matches('-');
    let mantissa = mantissa.strip_prefix('0').filter(|rest| rest.starts_with('.')).unwrap_or(mantissa);
    Some(mantissa.len() - usize::from(mantissa.contains('.')) > LONGEST_PLAIN_DIGITS)
}
