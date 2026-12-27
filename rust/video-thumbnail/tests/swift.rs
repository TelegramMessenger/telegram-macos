mod common;

#[test]
fn recorded_answers_of_swift() {
    let recorded = include_str!("swift.txt");
    let mut count = 0;
    for (number, line) in recorded.lines().enumerate() {
        let (case, expected) = line.split_once('|').expect("a case and an answer");
        assert_eq!(common::answer(case, true), expected, "line {}", number + 1);
        count += 1;
    }
    assert!(count > 300);
}
