#[path = "../examples/common/mod.rs"]
mod common;

#[test]
fn recorded_answers() {
    let answers = include_str!("swift.txt");
    assert_eq!(answers.lines().count(), 400);
    for line in answers.lines() {
        let (input, expected) = line.split_once('\t').unwrap();
        assert_eq!(common::answer(input), expected, "{input}");
    }
}
