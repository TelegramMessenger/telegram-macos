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

#[test]
fn canonical_encoding_and_non_ascii_collision_checks() {
    let mixed = Value::Map(vec![
        (Value::Null, Value::Unsigned(0)),
        (Value::Flag(true), Value::Unsigned(1)),
        (Value::Flag(false), Value::Unsigned(2)),
        (Value::List(vec![Value::Unsigned(1)]), Value::Unsigned(3)),
        (Value::Map(vec![]), Value::Unsigned(4)),
        (Value::Text("bb".into()), Value::Unsigned(5)),
        (Value::Text("a".into()), Value::Unsigned(6)),
        (Value::Bytes(vec![1, 2]), Value::Unsigned(7)),
        (Value::Bytes(vec![9]), Value::Unsigned(8)),
        (Value::Negative(24), Value::Unsigned(9)),
        (Value::Unsigned(u64::MAX), Value::Unsigned(10)),
        (Value::Unsigned(23), Value::Unsigned(11)),
    ]);
    assert_eq!(
        mixed.encode(),
        [
            0xac, 0x17, 0x0b, 0x1b, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x0a, 0x38,
            0x18, 0x09, 0x41, 0x09, 0x08, 0x42, 0x01, 0x02, 0x07, 0x61, b'a', 0x06, 0x62, b'b',
            b'b', 0x05, 0x81, 0x01, 0x03, 0xa0, 0x04, 0xf4, 0x02, 0xf5, 0x01, 0xf6, 0x00,
        ]
    );

    let duplicate_keys = Value::Map(vec![
        (Value::Unsigned(2), Value::Unsigned(9)),
        (Value::Unsigned(1), Value::Unsigned(1)),
        (Value::Unsigned(1), Value::Unsigned(2)),
    ]);
    assert_eq!(
        duplicate_keys.encode(),
        [0xa3, 0x01, 0x01, 0x01, 0x02, 0x02, 0x09]
    );

    let kelvin_collides_with_ascii_k = [0xa2, 0x61, b'K', 0x01, 0x63, 0xe2, 0x84, 0xaa, 0x02];
    assert_eq!(Value::decode(&kelvin_collides_with_ascii_k), None);

    let invalid_utf8_distinct = [0xa2, 0x61, 0x80, 0x01, 0x61, 0x81, 0x02];
    assert_eq!(Value::decode(&invalid_utf8_distinct), None);
}

#[test]
fn map_equality_is_symmetric_with_duplicate_keys() {
    let dup = Value::Map(vec![
        (Value::Unsigned(1), Value::Unsigned(10)),
        (Value::Unsigned(1), Value::Unsigned(10)),
    ]);
    let distinct = Value::Map(vec![
        (Value::Unsigned(1), Value::Unsigned(10)),
        (Value::Unsigned(2), Value::Unsigned(20)),
    ]);
    let diff_value = Value::Map(vec![
        (Value::Unsigned(1), Value::Unsigned(10)),
        (Value::Unsigned(1), Value::Unsigned(20)),
    ]);
    let reordered = Value::Map(vec![
        (Value::Unsigned(1), Value::Unsigned(20)),
        (Value::Unsigned(1), Value::Unsigned(10)),
    ]);
    assert_ne!(dup, distinct);
    assert_ne!(distinct, dup);
    assert_ne!(dup, diff_value);
    assert_ne!(diff_value, dup);
    assert_eq!(diff_value, reordered);
    assert_eq!(reordered, diff_value);
}
