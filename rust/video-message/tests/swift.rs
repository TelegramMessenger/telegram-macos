#![forbid(unsafe_code)]
mod common;
#[test]
fn recorded() {
    let answers = include_str!("swift.txt");
    assert_eq!(answers.lines().count(), 480);
    for (i, line) in answers.lines().enumerate() {
        assert_eq!(line, common::answer(i), "{i}")
    }
}
