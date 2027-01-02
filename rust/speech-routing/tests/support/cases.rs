/// A recorded text: every sign that the records use themselves, and every letter that is hard to see, is `{its code}`.
pub fn text(field: &str) -> String {
    let mut parts = field.split('{');
    let mut text = parts.next().unwrap_or_default().to_owned();
    for part in parts {
        let (code, rest) = part.split_once('}').expect("a code");
        text.extend(u32::from_str_radix(code, 16).ok().and_then(char::from_u32));
        text.push_str(rest);
    }
    text
}

pub fn number(field: &str) -> Option<f64> {
    (field != "~").then(|| f64::from_bits(u64::from_str_radix(field, 16).expect("the bits of a number")))
}

/// Checks each recorded case against the answer that Swift gave.
pub fn repeat(records: &str, answer: impl Fn(&[&str]) -> String) {
    for (number, line) in records.lines().enumerate() {
        let (case, expected) = line.split_once('\t').expect("a case and its answer");
        let fields: Vec<&str> = case.split('|').collect();
        assert_eq!(answer(&fields), text(expected), "case {}: {case}", number + 1);
    }
}
