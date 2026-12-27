#![forbid(unsafe_code)]

use telegram_phone_numbers::PhoneNumber;

fn read(field: &str) -> String {
    let mut parts = field.split("\\u{");
    let mut text = parts.next().unwrap().to_owned();
    for part in parts {
        let (code, rest) = part.split_once('}').unwrap();
        text.push(char::from_u32(u32::from_str_radix(code, 16).unwrap()).unwrap());
        text.push_str(rest);
    }
    text
}

fn field(field: &str) -> Option<&str> {
    Some(field).filter(|&field| field != "-")
}

#[test]
fn every_text_is_read_as_in_swift() {
    let mut numbers = 0;
    for line in include_str!("swift.txt").lines() {
        let [text, international, region] = line.split('\t').collect::<Vec<_>>().try_into().unwrap();
        let number = PhoneNumber::new(&read(text));
        assert_eq!(number.as_ref().map(PhoneNumber::international), field(international).map(read), "{text}");
        assert_eq!(number.as_ref().and_then(PhoneNumber::region_code), field(region), "{text}");
        numbers += usize::from(number.is_some());
    }
    assert_eq!(numbers, 2_508);
}
