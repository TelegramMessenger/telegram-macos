mod common;

#[test]
fn recorded_messages() {
    for line in include_str!("swift.txt").lines() {
        let (input, expected) = line.split_once('|').unwrap();
        assert_eq!(common::answer(input).as_deref().unwrap_or("-"), expected, "{input}");
    }
}
