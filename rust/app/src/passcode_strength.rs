use telegram_passcode_strength::{bits, level};

fn estimate(kind: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 8 {
        return false;
    }
    let Ok(text) = std::str::from_utf8(input) else {
        return false;
    };
    let value = match kind {
        0 => bits(text),
        1 => f64::from(level(text)),
        _ => return false,
    };
    output.copy_from_slice(&value.to_ne_bytes());
    true
}

loom_bridge::border! {
    fill telegram_passcode_strength = estimate;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn estimates_passcode_strength_through_border() {
        let mut out = [0u8; 8];
        assert!(estimate(0, b"", &mut out));
        assert_eq!(f64::from_ne_bytes(out), 0.0);
        assert!(estimate(1, b"", &mut out));
        assert_eq!(f64::from_ne_bytes(out), 0.0);
        assert!(estimate(1, b"password", &mut out));
        assert_eq!(f64::from_ne_bytes(out), 1.0);
        assert!(estimate(1, b"X7#kP2!mQ9@zW4$v", &mut out));
        assert_eq!(f64::from_ne_bytes(out), 3.0);
    }
}
