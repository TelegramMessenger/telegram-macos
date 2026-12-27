use telegram_security_key_cbor::Value;

#[test]
fn answers_recorded_from_swift() {
    for line in include_str!("swift.txt").lines() {
        let (input, expected) = line.split_once(' ').expect("two words");
        let bytes: Vec<u8> = (0..input.len())
            .step_by(2)
            .map(|at| u8::from_str_radix(&input[at..at + 2], 16).expect("hex"))
            .collect();
        let found = Value::decode(&bytes).map_or_else(
            || "-".to_owned(),
            |value| {
                value
                    .encode()
                    .iter()
                    .map(|byte| format!("{byte:02x}"))
                    .collect()
            },
        );
        assert_eq!(found, expected, "{input}");
    }
}

#[test]
fn a_value_is_found_by_its_key() {
    let map = Value::decode(&[0xa2, 0x01, 0xf5, 0x62, 0x69, 0x64, 0x41, 0x07]).expect("a map");
    assert_eq!(map.get(&Value::Unsigned(1)), Some(&Value::Flag(true)));
    assert_eq!(
        map.get(&Value::Text("id".to_owned())),
        Some(&Value::Bytes(vec![7]))
    );
    assert_eq!(map.get(&Value::Negative(1)), None);
}
