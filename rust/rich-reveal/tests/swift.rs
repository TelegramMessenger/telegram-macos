//! Answers of the Swift code of the app, recorded by compare.py.

#[path = "../examples/compare.rs"]
#[allow(dead_code)]
mod compare;

#[test]
fn the_recorded_answers_of_swift() {
    let lines = include_str!("swift.txt").lines();
    assert!(lines.clone().count() > 40);
    for line in lines {
        let (input, expected) = line.split_once('|').unwrap();
        assert_eq!(compare::answer(input), expected, "{input}");
    }
}
