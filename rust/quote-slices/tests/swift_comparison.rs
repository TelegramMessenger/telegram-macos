#![forbid(unsafe_code)]

use telegram_quote_slices::project_words;

fn words(line: &str) -> Vec<u32> {
    line.split_ascii_whitespace()
        .map(|word| u32::from_str_radix(word, 16).unwrap())
        .collect()
}

#[test]
fn compares_with_recorded_swift_replies() {
    let mut count = 0;
    for line in include_str!("swift-fixtures.txt").lines() {
        let (name, words_and_reply) = line.split_once('|').unwrap();
        let (input, reply) = words_and_reply.split_once('|').unwrap();
        assert_eq!(
            project_words(&words(input)).unwrap(),
            words(reply),
            "{name}"
        );
        count += 1;
    }
    assert_eq!(count, 26);
}
