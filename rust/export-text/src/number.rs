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

pub(crate) fn write_number(value: f64, out: &mut Vec<u8>) {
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
