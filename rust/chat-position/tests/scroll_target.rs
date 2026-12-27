#![forbid(unsafe_code)]

#[path = "scroll_target_line.rs"]
mod line;

#[test]
fn recorded_swift_answers() {
    for (number, row) in include_str!("scroll_target.txt").lines().enumerate() {
        let (input, answer) = row.split_once('\t').unwrap();
        assert_eq!(line::answer(input), answer, "line {}", number + 1);
    }
}
