mod common;

#[test]
fn answers_of_swift() {
    let lines: Vec<&str> = include_str!("swift.txt").lines().collect();
    assert_eq!(lines.len(), 600);
    for pair in lines.chunks(2) {
        assert_eq!(common::answer(pair[0]), pair[1], "{}", pair[0]);
    }
}
