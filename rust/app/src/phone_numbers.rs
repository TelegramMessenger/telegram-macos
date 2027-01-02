use telegram_phone_numbers::{PhoneNumber, shown};

pub(crate) fn answer(action: u8, text: &[u8]) -> Option<Vec<u8>> {
    let text = std::str::from_utf8(text).ok()?;
    match action {
        0 => Some(read(&PhoneNumber::new(text)?)),
        1 => shown(text).map(String::into_bytes),
        _ => None,
    }
}

fn read(number: &PhoneNumber) -> Vec<u8> {
    let mut answer = u32::from(number.calling_code()).to_le_bytes().to_vec();
    for text in [number.international().as_str(), number.region_code().unwrap_or_default()] {
        answer.extend((text.len() as u32).to_le_bytes());
        answer.extend(text.bytes());
    }
    answer
}

#[cfg(test)]
mod tests {
    use crate::helper_rules::rules;
    use loom_bridge::find;

    fn answer(id: u64, input: &[u8]) -> Option<Vec<u8>> {
        let answer = rules(id, input);
        (answer.state == 0).then(|| find::<Vec<u8>>(answer.id).unwrap().as_ref().clone())
    }

    fn ask(action: u8, text: &[u8]) -> Option<Vec<u8>> {
        answer(0, &[&[91, action], text].concat())
    }

    #[test]
    fn a_number_is_packed_and_shown() {
        let packed = b"\x07\0\0\0\x10\0\0\0+7 999 123-45-67\x02\0\0\0RU";
        assert_eq!(ask(0, b"79991234567").unwrap(), packed);
        assert_eq!(ask(0, b"7999").unwrap(), b"\x07\0\0\0\x06\0\0\0+7 999\0\0\0\0");
        assert_eq!(ask(1, b"88800326587").unwrap(), b"+888 00326587");
    }

    #[test]
    fn other_input_is_refused() {
        for text in [&b""[..], b"42", b"7999\xFF1234567", &[b'7'; 1 << 20]] {
            assert!(ask(0, text).is_none() && ask(1, text).is_none());
        }
        assert!(ask(2, b"79991234567").is_none());
        assert!(answer(0, &[91]).is_none());
        assert!(answer(1, b"\x5B\x0079991234567").is_none());
    }
}
