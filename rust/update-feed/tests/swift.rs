use telegram_update_feed::{Item, parse};

fn from_hex(text: &str) -> Vec<u8> {
    text.as_bytes()
        .as_chunks::<2>()
        .0
        .iter()
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
        .collect()
}

fn append_string(output: &mut Vec<u8>, value: &str) {
    output.extend(u32::try_from(value.len()).unwrap().to_le_bytes());
    output.extend(value.as_bytes());
}

fn flatten(items: &[Item<'_>]) -> Vec<u8> {
    let count = items
        .iter()
        .map(|item| item.enclosures.len())
        .sum::<usize>();
    let mut output = u32::try_from(count).unwrap().to_le_bytes().to_vec();
    for item in items {
        for enclosure in &item.enclosures {
            append_string(&mut output, &item.notes);
            append_string(&mut output, &item.minimum_system);
            output.extend(u32::try_from(enclosure.len()).unwrap().to_le_bytes());
            let mut attributes = enclosure.iter().collect::<Vec<_>>();
            attributes.sort_unstable_by_key(|attr| attr.0);
            for (key, value) in attributes {
                append_string(&mut output, key);
                append_string(&mut output, value);
            }
        }
    }
    output
}

#[test]
fn matches_recorded_swift_parser_results() {
    for (index, line) in include_str!("fixtures/swift.tsv").lines().enumerate() {
        let (input, swift) = line.split_once('\t').unwrap();
        let data = from_hex(input);
        let rust = parse(&data);
        if swift == "-" {
            assert!(rust.is_err(), "case {index}: Swift refused input");
        } else {
            assert_eq!(
                rust.as_deref().map(flatten),
                Ok(from_hex(swift)),
                "case {index}"
            );
        }
    }
}
