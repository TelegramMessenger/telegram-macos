//! `swift.txt`: cases of `compare.py`, each with the answers of the Swift file.
mod common;

#[test]
fn recorded_swift_answers() {
    for (number, record) in include_str!("swift.txt").lines().enumerate() {
        let (case, swift) = record.split_once(" = ").unwrap();
        assert_eq!(common::answer(case), swift, "line {}: {case}", number + 1);
    }
}
