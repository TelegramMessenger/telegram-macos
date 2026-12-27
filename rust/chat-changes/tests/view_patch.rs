#![forbid(unsafe_code)]

#[path = "view_patch_line.rs"]
mod line;

#[test]
fn recorded_swift_answers() {
    let rows = include_str!("view_patch.txt").lines();
    let mut checked = 0;
    for (number, row) in rows.enumerate() {
        let (input, answer) = row.split_once('\t').unwrap();
        assert_eq!(line::answer(input), answer, "line {}", number + 1);
        checked += 1;
    }
    assert!(checked > 100);
}
