pub(crate) fn write_integer(value: i64, out: &mut Vec<u8>) {
    let mut digits = [0; 20];
    let mut start = digits.len();
    let mut rest = value.unsigned_abs();
    if value < 0 {
        out.push(b'-');
    }
    loop {
        start -= 1;
        digits[start] = b'0' + (rest % 10) as u8;
        rest /= 10;
        if rest == 0 {
            return out.extend_from_slice(&digits[start..]);
        }
    }
}

use std::fmt::Write;

const MAX_EXACT_INTEGER: f64 = 9_007_199_254_740_992.0;

struct StackBuf {
    bytes: [u8; 32],
    len: usize,
}

impl Write for StackBuf {
    fn write_str(&mut self, text: &str) -> std::fmt::Result {
        let bytes = text.as_bytes();
        if bytes.len() > self.bytes.len() - self.len {
            return Err(std::fmt::Error);
        }
        self.bytes[self.len..self.len + bytes.len()].copy_from_slice(bytes);
        self.len += bytes.len();
        Ok(())
    }
}

fn parse_exponent(bytes: &[u8]) -> i32 {
    let (negative, rest) = match bytes.split_first() {
        Some((b'-', rest)) => (true, rest),
        Some((b'+', rest)) => (false, rest),
        _ => (false, bytes),
    };
    let mut value: i32 = 0;
    for &byte in rest {
        if !byte.is_ascii_digit() {
            return 0;
        }
        let Some(next) = value.checked_mul(10).and_then(|v| v.checked_add(i32::from(byte - b'0'))) else {
            return 0;
        };
        value = next;
    }
    if negative { -value } else { value }
}

pub(crate) fn write_number(value: f64, out: &mut Vec<u8>) {
    let abs = value.abs();
    if value.is_finite() && abs <= MAX_EXACT_INTEGER && abs.fract() == 0.0 {
        if value.is_sign_negative() {
            out.push(b'-');
        }
        return write_integer(abs as i64, out);
    }
    let mut buf = StackBuf { bytes: [0; 32], len: 0 };
    let _ = write!(&mut buf, "{abs:.16e}");
    let formatted = &buf.bytes[..buf.len];
    let (mantissa, exp_bytes) = match formatted.iter().position(|&byte| byte == b'e') {
        Some(pos) => (&formatted[..pos], &formatted[pos + 1..]),
        None => (formatted, &b"0"[..]),
    };
    let exponent = parse_exponent(exp_bytes);
    let mut digits_buf = [0u8; 20];
    let mut digits_len = 0;
    for &byte in mantissa {
        if byte.is_ascii_digit() && digits_len < digits_buf.len() {
            digits_buf[digits_len] = byte;
            digits_len += 1;
        }
    }
    while digits_len > 0 && digits_buf[digits_len - 1] == b'0' {
        digits_len -= 1;
    }
    let digits = &digits_buf[..digits_len];
    if value.is_sign_negative() {
        out.push(b'-');
    }
    let fraction = |digits: &[u8], out: &mut Vec<u8>| {
        if !digits.is_empty() {
            out.push(b'.');
            out.extend_from_slice(digits);
        }
    };
    match exponent {
        _ if digits.is_empty() => out.push(b'0'),
        -4..0 => {
            out.extend_from_slice(b"0.");
            out.resize(out.len() + (-1 - exponent) as usize, b'0');
            out.extend_from_slice(digits);
        }
        0..17 => {
            let whole = exponent as usize + 1;
            if let Some((whole, rest)) = digits.split_at_checked(whole) {
                out.extend_from_slice(whole);
                fraction(rest, out);
            } else {
                out.extend_from_slice(digits);
                out.resize(out.len() + whole - digits.len(), b'0');
            }
        }
        _ => {
            let (first, rest) = digits.split_at(1);
            out.extend_from_slice(first);
            fraction(rest, out);
            out.extend_from_slice(if exponent < 0 { b"e-" } else { b"e+" });
            if exponent.abs() < 10 {
                out.push(b'0');
            }
            write_integer(exponent.abs().into(), out);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_write_number(value: f64, out: &mut Vec<u8>) {
        let scientific = format!("{:.16e}", value.abs());
        let (digits, exponent) = scientific.split_once('e').unwrap_or((&scientific, "0"));
        let exponent: i32 = exponent.parse().unwrap_or(0);
        let digits: String = digits.chars().filter(char::is_ascii_digit).collect();
        let digits = digits.trim_end_matches('0');
        if value.is_sign_negative() {
            out.push(b'-');
        }
        let fraction = |digits: &str, out: &mut Vec<u8>| {
            if !digits.is_empty() {
                out.push(b'.');
                out.extend_from_slice(digits.as_bytes());
            }
        };
        match exponent {
            _ if digits.is_empty() => out.push(b'0'),
            -4..0 => {
                out.extend_from_slice(b"0.");
                out.resize(out.len() + (-1 - exponent) as usize, b'0');
                out.extend_from_slice(digits.as_bytes());
            }
            0..17 => {
                let whole = exponent as usize + 1;
                if let Some((whole, rest)) = digits.split_at_checked(whole) {
                    out.extend_from_slice(whole.as_bytes());
                    fraction(rest, out);
                } else {
                    out.extend_from_slice(digits.as_bytes());
                    out.resize(out.len() + whole - digits.len(), b'0');
                }
            }
            _ => {
                let (first, rest) = digits.split_at(1);
                out.extend_from_slice(first.as_bytes());
                fraction(rest, out);
                out.extend_from_slice(if exponent < 0 { b"e-" } else { b"e+" });
                if exponent.abs() < 10 {
                    out.push(b'0');
                }
                write_integer(exponent.abs().into(), out);
            }
        }
    }

    #[test]
    fn write_number_matches_reference_across_integers_floats_and_edges() {
        let cases = [
            0.0,
            -0.0,
            1.0,
            -1.0,
            42.0,
            -12345.0,
            9_007_199_254_740_991.0,
            9_007_199_254_740_992.0,
            -9_007_199_254_740_992.0,
            9_007_199_254_740_994.0,
            1e15,
            1e16,
            1e16 + 2.0,
            1e17,
            -1e17,
            0.1,
            0.2,
            0.125,
            -1234.5,
            41.311081,
            0.0001,
            1e-4,
            9.999999999999999e-5,
            1e-5,
            1e-7,
            1e-10,
            5e-324,
            f64::MIN_POSITIVE,
            f64::MAX,
            f64::MIN,
            f64::EPSILON,
            f64::NAN,
            -f64::NAN,
            f64::INFINITY,
            f64::NEG_INFINITY,
        ];
        let mut expected = Vec::new();
        let mut actual = Vec::new();
        for value in cases {
            expected.clear();
            actual.clear();
            reference_write_number(value, &mut expected);
            write_number(value, &mut actual);
            assert_eq!(actual, expected, "{value:?}");
        }
        let mut state = 0x9e37_79b9_7f4a_7c15u64;
        for i in 0..10_000 {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            let value = match i % 4 {
                0 => (state as i64 % 1_000_000) as f64,
                1 => f64::from_bits(state),
                2 => (state as f64) * 1e-12,
                _ => ((state as i64) as f64) * 1e-3,
            };
            expected.clear();
            actual.clear();
            reference_write_number(value, &mut expected);
            write_number(value, &mut actual);
            assert_eq!(actual, expected, "case {i} {value:?}");
        }
        assert_eq!(parse_exponent(b"-324"), -324);
        assert_eq!(parse_exponent(b"+12"), 12);
        assert_eq!(parse_exponent(b"0"), 0);
        assert_eq!(parse_exponent(b"12x"), 0);
        assert_eq!(parse_exponent(b"99999999999999"), 0);
        let mut buf = StackBuf { bytes: [0; 32], len: 30 };
        assert!(buf.write_str("abc").is_err());
        assert_eq!(buf.len, 30);
    }
}
