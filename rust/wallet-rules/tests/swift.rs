mod common;

#[test]
fn recorded_answers() {
    for line in include_str!("swift.txt").lines() {
        let (input, expected) = line.strip_suffix('|').unwrap().split_once('\t').unwrap();
        assert_eq!(common::answer(input).unwrap(), expected, "{input}");
    }
}
